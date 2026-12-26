"""Safe project & file builder (`fs.write_file`, `project.create`) with HTML5 games (`V2.2C`)."""

from __future__ import annotations

import difflib
import json
import os
import re
import tempfile
from collections.abc import Mapping, Sequence
from dataclasses import dataclass
from pathlib import Path
from typing import TYPE_CHECKING, Any

from echo_core.cognitive.router import ModelTierRouter
from echo_core.cognitive.types import ChatMessage, ChatRole, LLMRequestConfig, ModelTier

if TYPE_CHECKING:
    from echo_core.security.gate import SecurityGate

_MAX_WRITE_FILE_BYTES = 512 * 1024
_MAX_PROJECT_TOTAL_BYTES = 1024 * 1024
_JSON_FENCE_RE = re.compile(r"^\s*```(?:json)?\s*|\s*```\s*$", re.IGNORECASE)

_ALLOWED_TEXT_EXTENSIONS: frozenset[str] = frozenset(
    {
        ".html",
        ".htm",
        ".css",
        ".js",
        ".mjs",
        ".ts",
        ".tsx",
        ".jsx",
        ".py",
        ".md",
        ".txt",
        ".json",
        ".swift",
        ".yaml",
        ".yml",
        ".toml",
        ".csv",
        ".svg",
    }
)

_BUILD_VERB_PREFIXES: tuple[str, ...] = (
    "create ",
    "build ",
    "make ",
    "generate ",
    "develop ",
    "design ",
)

_QUESTION_PREFIXES: tuple[str, ...] = (
    "how ",
    "why ",
    "what ",
    "when ",
    "where ",
    "who ",
    "explain ",
    "describe ",
    "tell me ",
)

_PROJECT_NOUN_KEYWORDS: tuple[str, ...] = (
    "game",
    "snake",
    "tetris",
    "pong",
    "breakout",
    "tic tac toe",
    "tic-tac-toe",
    "puzzle",
    "quiz",
    "calculator",
    "timer",
    "pomodoro",
    "todo",
    "to-do",
    "website",
    "webpage",
    "web page",
    "web app",
    "webapp",
    "landing page",
    "portfolio",
    "dashboard",
    "project",
    "app",
)


@dataclass(frozen=True, slots=True)
class ProjectFileDraft:
    """Single validated text file draft inside a generated project bundle."""

    relative_path: str
    content: str


@dataclass(frozen=True, slots=True)
class ProjectBuildGoalMatch:
    """Parsed user intent to build a runnable project or game under a safe folder."""

    title: str
    slug: str
    root_hint: str | None


@dataclass(frozen=True, slots=True)
class BuiltProjectBundle:
    """Complete multi-file bundle ready for `project.create` execution."""

    title: str
    entry_file: str
    files: tuple[ProjectFileDraft, ...]
    used_llm: bool


def validate_safe_relative_path(raw_relative: str) -> str:
    """Ensure a file path inside a generated project is cleanly relative and non-escaping."""
    if not isinstance(raw_relative, str) or not raw_relative.strip():
        raise ValueError("Relative file path must be a non-empty string.")
    cleaned = raw_relative.strip()
    if "\x00" in cleaned or "\\" in cleaned or cleaned.startswith(("/", "~")):
        raise ValueError(f"Unsafe relative path '{cleaned}'.")
    parts = [part for part in cleaned.split("/") if part]
    if not parts or any(part in {".", ".."} or part.startswith(".") for part in parts):
        raise ValueError(
            f"Relative path '{cleaned}' contains forbidden traversal or dot segment."
        )
    suffix = Path(parts[-1]).suffix.lower()
    if suffix not in _ALLOWED_TEXT_EXTENSIONS:
        raise ValueError(
            f"Unsupported text extension '{suffix or '<none>'}' for '{cleaned}'."
        )
    return "/".join(parts)


def validate_write_target_extension(target: Path) -> None:
    """Reject writing hidden files or arbitrary binary/executable scripts via `fs.write_file`."""
    if target.name.startswith("."):
        raise ValueError("Refusing to write hidden dotfile via fs.write_file.")
    suffix = target.suffix.lower()
    if suffix not in _ALLOWED_TEXT_EXTENSIONS:
        raise ValueError(
            f"File extension '{suffix or '<none>'}' is not on the safe text allowlist."
        )


def atomic_write_utf8(
    target: Path,
    content: str,
    *,
    max_bytes: int = _MAX_WRITE_FILE_BYTES,
) -> int:
    """Write UTF-8 text atomically within `target.parent` after validating byte bounds."""
    encoded = content.encode("utf-8")
    if len(encoded) > max_bytes:
        raise ValueError(f"File '{target.name}' exceeds {max_bytes} byte write limit.")
    target.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(prefix=".echo_tmp_", dir=str(target.parent))
    tmp_path = Path(tmp_name)
    try:
        with os.fdopen(fd, "wb") as handle:
            handle.write(encoded)
            handle.flush()
            os.fsync(handle.fileno())
        os.chmod(tmp_path, 0o644)
        os.replace(tmp_path, target)
    except Exception:
        if tmp_path.exists():
            tmp_path.unlink(missing_ok=True)
        raise
    return len(encoded)


def slugify_project_name(raw: str) -> str:
    """Normalize a project/game description into a clean folder slug."""
    cleaned = raw.lower().strip()
    cleaned = re.sub(
        r"^(?:please\s+|can you\s+|could you\s+)?"
        r"(?:create|build|make|generate|develop|design)\s+(?:a|an|me|the)?\s*",
        "",
        cleaned,
    )
    cleaned = re.sub(
        r"\s+(?:on\s+(?:my\s+)?(?:desktop|documents|downloads)"
        r"|in\s+(?:desktop|documents|downloads))\s*$",
        "",
        cleaned,
    )
    slug = re.sub(r"[^a-z0-9]+", "-", cleaned).strip("-")
    if not slug:
        return "echo-project"
    return slug[:48].strip("-") or "echo-project"


def detect_project_build_goal(goal: str) -> ProjectBuildGoalMatch | None:
    """Return a `ProjectBuildGoalMatch` for imperative project/game creation commands."""
    trimmed = goal.strip()
    if not trimmed:
        return None
    lower = trimmed.lower()
    if any(lower.startswith(q) for q in _QUESTION_PREFIXES) or "?" in trimmed:
        return None

    stripped_polite = re.sub(
        r"^(?:can you please\s+|could you please\s+|can you\s+|could you\s+|please\s+)",
        "",
        lower,
    ).strip()
    if not any(stripped_polite.startswith(prefix) for prefix in _BUILD_VERB_PREFIXES):
        return None
    if not any(noun in stripped_polite for noun in _PROJECT_NOUN_KEYWORDS):
        return None

    root_hint: str | None = None
    for candidate in ("desktop", "documents", "downloads"):
        if candidate in stripped_polite:
            root_hint = candidate.capitalize()
            break

    slug = slugify_project_name(stripped_polite)
    title = " ".join(word.capitalize() for word in slug.split("-")) or "ECHO Project"
    return ProjectBuildGoalMatch(title=title, slug=slug, root_hint=root_hint)


def build_fallback_project_bundle(goal: str, *, title: str | None = None) -> BuiltProjectBundle:
    """Build a polished, complete, zero-dependency HTML5 game or interactive app bundle."""
    lower = goal.lower()
    if "snake" in lower:
        resolved_title = title or "Snake Game"
        html = _SNAKE_GAME_HTML
    elif "tic tac toe" in lower or "tic-tac-toe" in lower or "xo" in lower:
        resolved_title = title or "Tic Tac Toe"
        html = _TIC_TAC_TOE_HTML
    elif "calculator" in lower or "calc" in lower:
        resolved_title = title or "ECHO Calculator"
        html = _CALCULATOR_APP_HTML
    else:
        resolved_title = title or "Arcade Pong"
        html = _ARCADE_PONG_HTML.replace("__APP_TITLE__", resolved_title)

    readme = (
        f"# {resolved_title}\n\n"
        f"Generated locally by **ECHO** for `{goal.strip()}`.\n\n"
        "Open `index.html` in any browser to run immediately with zero dependencies.\n"
    )
    return BuiltProjectBundle(
        title=resolved_title,
        entry_file="index.html",
        files=(
            ProjectFileDraft(relative_path="index.html", content=html),
            ProjectFileDraft(relative_path="README.md", content=readme),
        ),
        used_llm=False,
    )


def _extract_json_payload(raw_text: str) -> str:
    cleaned = _JSON_FENCE_RE.sub("", raw_text.strip()).strip()
    start = cleaned.find("{")
    if start == -1:
        return cleaned
    depth = 0
    in_string = False
    escaped = False
    for idx in range(start, len(cleaned)):
        ch = cleaned[idx]
        if escaped:
            escaped = False
            continue
        if ch == "\\" and in_string:
            escaped = True
            continue
        if ch == '"':
            in_string = not in_string
            continue
        if not in_string:
            if ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
                if depth == 0:
                    return cleaned[start : idx + 1]
    return cleaned


async def generate_project_bundle(
    goal: str,
    *,
    title: str,
    router: ModelTierRouter | None = None,
    tier: ModelTier | None = None,
) -> BuiltProjectBundle:
    """Synthesize a runnable multi-file project using `ModelTierRouter` with offline fallback."""
    if router is not None:
        directive = (
            "You are ECHO's Project Builder. Generate a COMPLETE, RUNNABLE project.\n"
            "Prefer an interactive self-contained HTML5/CSS/JS `index.html` entry file when "
            "building a game, calculator, timer, or web app so it runs immediately in Safari.\n"
            "Return STRICT JSON ONLY matching:\n"
            '{"title": "<short project title>", "entry_file": "index.html", '
            '"files": [{"relative_path": "index.html", "content": "<code>"}, '
            '{"relative_path": "README.md", "content": "<instructions>"}]}\n'
            "Rules: no placeholders or TODOs, relative paths only (no ..), max 6 files."
        )
        config = LLMRequestConfig(
            tier=tier or router.config.default_tier,
            temperature=0.2,
            max_tokens=3200,
            system_prompt=directive,
        )
        try:
            chunks: list[str] = []
            async for chunk in router.stream_chat(
                [ChatMessage(role=ChatRole.USER, content=f"Build project: {goal}")],
                config=config,
            ):
                if chunk.delta_text:
                    chunks.append(chunk.delta_text)
            parsed_raw = _extract_json_payload("".join(chunks))
            payload = json.loads(parsed_raw)
            if isinstance(payload, Mapping) and isinstance(payload.get("files"), Sequence):
                drafts: list[ProjectFileDraft] = []
                seen_paths: set[str] = set()
                for item in payload["files"][:8]:
                    if not isinstance(item, Mapping):
                        continue
                    rel = validate_safe_relative_path(str(item.get("relative_path") or ""))
                    content = str(item.get("content") or "")
                    if not content.strip() or rel in seen_paths:
                        continue
                    seen_paths.add(rel)
                    drafts.append(ProjectFileDraft(relative_path=rel, content=content))
                if drafts and any(len(d.content.strip()) >= 80 for d in drafts):
                    raw_entry = str(payload.get("entry_file") or drafts[0].relative_path).strip()
                    entry = raw_entry if raw_entry in seen_paths else drafts[0].relative_path
                    bundle_title = str(payload.get("title") or title).strip()[:120] or title
                    return BuiltProjectBundle(
                        title=bundle_title,
                        entry_file=entry,
                        files=tuple(drafts),
                        used_llm=True,
                    )
        except Exception:
            pass

    return build_fallback_project_bundle(goal, title=title)


_OUTER_CODE_FENCE_RE = re.compile(
    r"^\s*```[a-zA-Z0-9_-]*\s*\n(.*?)\n?```\s*$",
    re.DOTALL,
)


def strip_outer_code_fences(raw_text: str) -> str:
    """Strip an outer Markdown ```lang ... ``` wrapper from generated file content."""
    text = raw_text.strip()
    match = _OUTER_CODE_FENCE_RE.match(text)
    if match is not None:
        return match.group(1)
    return raw_text.strip("\n")


async def propose_file_edit(
    *,
    target_name: str,
    existing_content: str,
    instruction: str,
    router: ModelTierRouter,
    tier: ModelTier | None = None,
) -> str:
    """Ask `ModelTierRouter` to update an existing workspace file according to `instruction`."""
    directive = (
        "You are ECHO's Code & Project Editor.\n"
        "Return ONLY the complete updated contents of the file requested by the user.\n"
        "Do NOT wrap the output in markdown backticks or explanatory prose.\n"
        "Preserve working parts of the file while applying the exact edit requested."
    )
    bounded_existing = existing_content[:48_000]
    prompt_body = (
        f"File: {target_name}\n"
        f"Edit instruction: {instruction.strip()}\n\n"
        f"Current content:\n{bounded_existing}"
    )
    config = LLMRequestConfig(
        tier=tier or router.config.default_tier,
        temperature=0.15,
        max_tokens=3600,
        system_prompt=directive,
    )
    chunks: list[str] = []
    async for chunk in router.stream_chat(
        [ChatMessage(role=ChatRole.USER, content=prompt_body)],
        config=config,
    ):
        if chunk.delta_text:
            chunks.append(chunk.delta_text)
    updated = strip_outer_code_fences("".join(chunks))
    if not updated.strip():
        raise ValueError("AI editor returned empty file contents.")
    if len(updated.encode("utf-8")) > _MAX_WRITE_FILE_BYTES:
        raise ValueError(f"Edited file exceeds {_MAX_WRITE_FILE_BYTES} byte safety limit.")
    return updated


def compute_unified_diff_preview(
    existing: str,
    updated: str,
    filename: str,
    *,
    max_lines: int = 18,
    max_chars: int = 700,
) -> str:
    """Build a bounded unified diff snippet suitable for ApprovalSheet display (`V2.7B`)."""
    diff_lines = list(
        difflib.unified_diff(
            existing.splitlines(),
            updated.splitlines(),
            fromfile=f"a/{filename}",
            tofile=f"b/{filename}",
            n=2,
            lineterm="",
        )
    )
    if not diff_lines:
        return "(no text changes)"
    clipped = diff_lines[:max_lines]
    if len(diff_lines) > max_lines:
        clipped.append(f"... (+{len(diff_lines) - max_lines} more diff lines)")
    text = "\n".join(clipped)
    if len(text) > max_chars:
        text = text[: max_chars - 3].rstrip() + "..."
    return text


_SKIP_WORKSPACE_DIRS: frozenset[str] = frozenset(
    {
        ".git",
        ".venv",
        "venv",
        "node_modules",
        ".build",
        "dist",
        "__pycache__",
        ".pytest_cache",
        ".ruff_cache",
    }
)


def gather_workspace_context_excerpts(
    folder: Path,
    query: str,
    *,
    security_gate: SecurityGate,
    max_files: int = 5,
    max_chars_per_file: int = 4000,
) -> list[tuple[Path, str]]:
    """Read up to `max_files` relevant allowed workspace text files safely (`V2.7B`)."""
    root = folder.resolve()
    if not root.is_dir():
        return []

    query_tokens = {
        tok for tok in re.findall(r"[a-z0-9_]+", query.lower()) if len(tok) >= 2
    }
    scored_files: list[tuple[int, int, str, Path, str]] = []

    for current_dir, dirnames, filenames in os.walk(root):
        dirnames[:] = sorted(
            d for d in dirnames if not d.startswith(".") and d not in _SKIP_WORKSPACE_DIRS
        )
        for fname in sorted(filenames):
            if fname.startswith("."):
                continue
            candidate = Path(current_dir) / fname
            if candidate.suffix.lower() not in _ALLOWED_TEXT_EXTENSIONS:
                continue
            try:
                validated = security_gate.validate_path(str(candidate))
                raw = validated.read_text(encoding="utf-8")
            except Exception:
                continue
            if len(raw) > _MAX_WRITE_FILE_BYTES:
                continue
            rel = str(validated.relative_to(root))
            lower_blob = f"{rel.lower()} {raw[:1200].lower()}"
            overlap = sum(1 for tok in query_tokens if tok in lower_blob)
            code_priority = (
                1
                if validated.suffix.lower() in {".py", ".js", ".ts", ".swift", ".html"}
                else 0
            )
            scored_files.append((overlap, code_priority, rel, validated, raw[:max_chars_per_file]))

    scored_files.sort(key=lambda item: (-item[0], -item[1], item[2]))
    return [(item[3], item[4]) for item in scored_files[: max(1, min(max_files, 8))]]


async def propose_workspace_edits(
    *,
    folder: Path,
    file_excerpts: Sequence[tuple[Path, str]],
    instruction: str,
    security_gate: SecurityGate,
    router: ModelTierRouter,
    tier: ModelTier | None = None,
    max_modified_files: int = 5,
) -> tuple[list[tuple[Path, str, str]], Path | None]:
    """Ask `ModelTierRouter` for a bounded multi-file edit + optional test script path (`V2.7B`)."""
    root = folder.resolve()
    files_context: list[str] = []
    for path_obj, excerpt in file_excerpts:
        rel = str(path_obj.resolve().relative_to(root))
        files_context.append(f"=== FILE: {rel} ===\n{excerpt}")

    directive = (
        "You are ECHO's Workspace Multi-File Code Editor.\n"
        "Return STRICT JSON ONLY matching:\n"
        '{"edits": [{"relative_path": "<path relative to folder>", '
        '"content": "<complete updated file contents>"}], '
        '"verify_entry": "<optional relative .py/.js/.mjs/.swift script to run, or null>"}\n'
        f"Modify at most {max_modified_files} existing text files inside the workspace. "
        "Do NOT wrap JSON in markdown fences or prose."
    )
    prompt = (
        f"Workspace folder: {root.name}\n"
        f"Instruction: {instruction.strip()}\n\n"
        + "\n\n".join(files_context)
    )
    config = LLMRequestConfig(
        tier=tier or router.config.default_tier,
        temperature=0.15,
        max_tokens=4096,
        system_prompt=directive,
    )
    chunks: list[str] = []
    async for chunk in router.stream_chat(
        [ChatMessage(role=ChatRole.USER, content=prompt)],
        config=config,
    ):
        if chunk.delta_text:
            chunks.append(chunk.delta_text)

    cleaned_json = _extract_json_payload("".join(chunks))
    try:
        parsed = json.loads(cleaned_json)
    except json.JSONDecodeError as exc:
        raise ValueError(f"Workspace AI editor returned invalid JSON: {exc}") from exc

    raw_edits = parsed.get("edits") if isinstance(parsed, Mapping) else None
    if not isinstance(raw_edits, list) or not raw_edits:
        raise ValueError("Workspace AI editor returned no edits.")

    results: list[tuple[Path, str, str]] = []
    seen_paths: set[Path] = set()
    for item in raw_edits[:max_modified_files]:
        if not isinstance(item, Mapping):
            continue
        rel_str = str(item.get("relative_path") or "").strip()
        raw_content = item.get("content")
        if not rel_str or not isinstance(raw_content, str):
            continue
        rel_path = Path(rel_str)
        if rel_path.is_absolute() or ".." in rel_path.parts:
            raise ValueError(f"Rejected unsafe relative workspace path '{rel_str}'.")
        candidate = (root / rel_path).resolve()
        try:
            candidate.relative_to(root)
        except ValueError as exc:
            raise ValueError(f"Edited path '{rel_str}' escapes workspace root.") from exc
        if candidate in seen_paths:
            continue
        seen_paths.add(candidate)

        validated = security_gate.validate_path(str(candidate))
        validate_write_target_extension(validated)
        if not validated.is_file():
            raise ValueError(f"Multi-file edit target '{rel_str}' does not exist.")
        updated_text = strip_outer_code_fences(raw_content)
        if not updated_text.strip():
            raise ValueError(f"Edited content for '{rel_str}' is empty.")
        if len(updated_text.encode("utf-8")) > _MAX_WRITE_FILE_BYTES:
            raise ValueError(f"Edited file '{rel_str}' exceeds size safety limit.")
        existing_text = validated.read_text(encoding="utf-8")
        if updated_text == existing_text:
            continue
        diff = compute_unified_diff_preview(existing_text, updated_text, rel_str)
        results.append((validated, updated_text, diff))

    if not results:
        raise ValueError("No effective file changes proposed for workspace edit.")

    verify_path: Path | None = None
    raw_verify = parsed.get("verify_entry") if isinstance(parsed, Mapping) else None
    if isinstance(raw_verify, str) and raw_verify.strip():
        v_rel = Path(raw_verify.strip())
        if not v_rel.is_absolute() and ".." not in v_rel.parts:
            v_cand = (root / v_rel).resolve()
            if (
                v_cand.is_file()
                and v_cand.suffix.lower() in {".py", ".js", ".mjs", ".swift"}
            ):
                try:
                    v_cand.relative_to(root)
                    verify_path = security_gate.validate_path(str(v_cand))
                except Exception:
                    verify_path = None
    return results, verify_path


def summarize_created_files_metadata(files: Sequence[Any]) -> str:
    """Compact human summary string for telemetry and approval UI."""
    names = [str(getattr(f, "relative_path", f.get("relative_path", ""))) for f in files[:6]]
    suffix = f" (+{len(files) - 6} more)" if len(files) > 6 else ""
    return ", ".join(names) + suffix


_SNAKE_GAME_HTML = """<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width,initial-scale=1" />
  <title>Snake — Built by ECHO</title>
  <style>
    :root { color-scheme: dark; }
    body {
      margin: 0; min-height: 100vh; display: grid; place-items: center;
      background: #0d1117; color: #e6edf3;
      font-family: -apple-system, BlinkMacSystemFont, sans-serif;
    }
    .card {
      padding: 22px; border-radius: 16px; background: #161b22;
      border: 1px solid #30363d; box-shadow: 0 20px 50px rgba(0,0,0,0.45);
      text-align: center;
    }
    .hud {
      display: flex; justify-content: space-between; align-items: center;
      margin-bottom: 12px; gap: 12px; font-size: 14px; font-weight: 600;
    }
    canvas {
      background: #090d13; border: 2px solid #2f81f7;
      border-radius: 10px; display: block;
    }
    button {
      margin-top: 12px; padding: 8px 18px; border-radius: 999px; border: 0;
      background: #2f81f7; color: #fff; font-weight: 600; cursor: pointer;
    }
    .hint { margin-top: 8px; font-size: 12px; color: #8b949e; }
  </style>
</head>
<body>
  <div class="card">
    <div class="hud">
      <span>Snake · Score: <strong id="score">0</strong></span>
      <span>Best: <strong id="best">0</strong></span>
    </div>
    <canvas id="board" width="400" height="400"></canvas>
    <button id="restart">Restart Game</button>
    <div class="hint">Use Arrow Keys or WASD to move · Space to pause</div>
  </div>
  <script>
    const canvas = document.getElementById("board");
    const ctx = canvas.getContext("2d");
    const scoreEl = document.getElementById("score");
    const bestEl = document.getElementById("best");
    const grid = 20, cells = 20;
    let snake, dir, nextDir, food, score, best = 0, paused = false, over = false, timer;

    function spawnFood() {
      let c;
      do {
        c = { x: Math.floor(Math.random() * cells), y: Math.floor(Math.random() * cells) };
      } while (snake.some(s => s.x === c.x && s.y === c.y));
      return c;
    }

    function reset() {
      snake = [{ x: 10, y: 10 }, { x: 9, y: 10 }, { x: 8, y: 10 }];
      dir = { x: 1, y: 0 };
      nextDir = dir;
      food = spawnFood();
      score = 0; paused = false; over = false;
      scoreEl.textContent = "0";
      if (timer) clearInterval(timer);
      timer = setInterval(tick, 115);
      draw();
    }

    function tick() {
      if (paused || over) return;
      dir = nextDir;
      const head = { x: snake[0].x + dir.x, y: snake[0].y + dir.y };
      const hitWall = head.x < 0 || head.y < 0 || head.x >= cells || head.y >= cells;
      const hitSelf = snake.some(s => s.x === head.x && s.y === head.y);
      if (hitWall || hitSelf) { over = true; draw(); return; }
      snake.unshift(head);
      if (head.x === food.x && head.y === food.y) {
        score += 10;
        best = Math.max(best, score);
        scoreEl.textContent = String(score);
        bestEl.textContent = String(best);
        food = spawnFood();
      } else {
        snake.pop();
      }
      draw();
    }

    function draw() {
      ctx.fillStyle = "#090d13";
      ctx.fillRect(0, 0, canvas.width, canvas.height);
      ctx.fillStyle = "#ff7b72";
      ctx.beginPath();
      ctx.arc(food.x * grid + grid / 2, food.y * grid + grid / 2, grid * 0.36, 0, Math.PI * 2);
      ctx.fill();
      snake.forEach((seg, idx) => {
        ctx.fillStyle = idx === 0 ? "#58a6ff" : "#1f6feb";
        ctx.fillRect(seg.x * grid + 2, seg.y * grid + 2, grid - 4, grid - 4);
      });
      if (over) {
        ctx.fillStyle = "rgba(0,0,0,0.62)";
        ctx.fillRect(0, 0, canvas.width, canvas.height);
        ctx.fillStyle = "#fff";
        ctx.font = "bold 24px -apple-system, sans-serif";
        ctx.textAlign = "center";
        ctx.fillText("Game Over — Click Restart", canvas.width / 2, canvas.height / 2);
      }
    }

    window.addEventListener("keydown", e => {
      const k = e.key.toLowerCase();
      if (k === " ") { paused = !paused; return; }
      const map = {
        arrowup: [0,-1], w: [0,-1], arrowdown: [0,1], s: [0,1],
        arrowleft: [-1,0], a: [-1,0], arrowright: [1,0], d: [1,0]
      };
      if (map[k]) {
        const [dx, dy] = map[k];
        if (dx !== -dir.x || dy !== -dir.y) nextDir = { x: dx, y: dy };
      }
    });
    document.getElementById("restart").addEventListener("click", reset);
    reset();
  </script>
</body>
</html>
"""

_TIC_TAC_TOE_HTML = """<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width,initial-scale=1" />
  <title>Tic Tac Toe — Built by ECHO</title>
  <style>
    body {
      margin: 0; min-height: 100vh; display: grid; place-items: center;
      background: #0d1117; color: #f0f6fc; font-family: -apple-system, sans-serif;
    }
    .card {
      padding: 24px; border-radius: 16px; background: #161b22;
      border: 1px solid #30363d; text-align: center;
    }
    .grid {
      display: grid; grid-template-columns: repeat(3, 92px);
      gap: 10px; margin: 16px auto;
    }
    .cell {
      width: 92px; height: 92px; border-radius: 12px;
      border: 1px solid #30363d; background: #0d1117; color: #58a6ff;
      font-size: 36px; font-weight: 700; cursor: pointer;
    }
    .cell.o { color: #ff7b72; }
    button.action {
      padding: 8px 18px; border-radius: 999px; border: 0;
      background: #2f81f7; color: #fff; font-weight: 600; cursor: pointer;
    }
  </style>
</head>
<body>
  <div class="card">
    <h2 style="margin:0 0 8px">Tic Tac Toe</h2>
    <div id="status">Your turn (X)</div>
    <div class="grid" id="grid"></div>
    <button class="action" id="reset">New Round</button>
  </div>
  <script>
    const wins = [[0,1,2],[3,4,5],[6,7,8],[0,3,6],[1,4,7],[2,5,8],[0,4,8],[2,4,6]];
    let board, over;
    const gridEl = document.getElementById("grid"), statusEl = document.getElementById("status");
    function winner(b) {
      for (const [a,c,d] of wins) {
        if (b[a] && b[a] === b[c] && b[a] === b[d]) return b[a];
      }
      return b.every(Boolean) ? "Draw" : null;
    }
    function render() {
      gridEl.innerHTML = "";
      board.forEach((v, i) => {
        const btn = document.createElement("button");
        btn.className = "cell " + (v === "O" ? "o" : "");
        btn.textContent = v || "";
        btn.onclick = () => move(i);
        gridEl.appendChild(btn);
      });
    }
    function move(i) {
      if (over || board[i]) return;
      board[i] = "X";
      let w = winner(board);
      if (!w) {
        const empty = board.map((v, idx) => v ? -1 : idx).filter(idx => idx >= 0);
        if (empty.length) board[empty[Math.floor(Math.random() * empty.length)]] = "O";
        w = winner(board);
      }
      if (w) { over = true; statusEl.textContent = w === "Draw" ? "Draw!" : w + " wins!"; }
      render();
    }
    function init() {
      board = Array(9).fill(""); over = false;
      statusEl.textContent = "Your turn (X)"; render();
    }
    document.getElementById("reset").onclick = init;
    init();
  </script>
</body>
</html>
"""

_CALCULATOR_APP_HTML = """<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width,initial-scale=1" />
  <title>Calculator — Built by ECHO</title>
  <style>
    body {
      margin: 0; min-height: 100vh; display: grid; place-items: center;
      background: #0d1117; color: #fff; font-family: -apple-system, sans-serif;
    }
    .calc {
      width: 280px; padding: 18px; border-radius: 18px;
      background: #161b22; border: 1px solid #30363d;
    }
    #display {
      width: 100%; box-sizing: border-box; padding: 14px; font-size: 28px;
      text-align: right; background: #090d13; color: #58a6ff;
      border: 1px solid #30363d; border-radius: 10px; margin-bottom: 12px;
    }
    .keys { display: grid; grid-template-columns: repeat(4, 1fr); gap: 8px; }
    button {
      height: 50px; border-radius: 10px; border: 0;
      background: #21262d; color: #fff; font-size: 18px; font-weight: 600; cursor: pointer;
    }
    button.op { background: #2f81f7; }
  </style>
</head>
<body>
  <div class="calc">
    <input id="display" readonly value="0" />
    <div class="keys" id="keys"></div>
  </div>
  <script>
    const disp = document.getElementById("display");
    const layout = ["7","8","9","/","4","5","6","*","1","2","3","-","C","0","=","+"];
    const keysEl = document.getElementById("keys");
    let expr = "";
    layout.forEach(k => {
      const b = document.createElement("button");
      b.textContent = k;
      if ("/*-+=".includes(k)) b.className = "op";
      b.onclick = () => {
        if (k === "C") { expr = ""; disp.value = "0"; return; }
        if (k === "=") {
          try {
            expr = String(Function('"use strict"; return (' + expr + ')')());
            disp.value = expr;
          }
          catch { disp.value = "Error"; expr = ""; }
          return;
        }
        expr += k; disp.value = expr;
      };
      keysEl.appendChild(b);
    });
  </script>
</body>
</html>
"""

_ARCADE_PONG_HTML = """<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width,initial-scale=1" />
  <title>__APP_TITLE__ — Built by ECHO</title>
  <style>
    body {
      margin: 0; min-height: 100vh; display: grid; place-items: center;
      background: #0d1117; color: #e6edf3;
      font-family: -apple-system, sans-serif; text-align: center;
    }
    .card {
      padding: 20px; border-radius: 16px; background: #161b22; border: 1px solid #30363d;
    }
    canvas {
      background: #090d13; border: 2px solid #2f81f7; border-radius: 10px;
      display: block; margin-top: 10px;
    }
  </style>
</head>
<body>
  <div class="card">
    <div style="font-weight:700">
      __APP_TITLE__ · You <span id="p1">0</span> : <span id="p2">0</span> Bot
    </div>
    <canvas id="c" width="520" height="320"></canvas>
    <div style="margin-top:8px;font-size:12px;color:#8b949e">
      Move mouse or Up/Down arrows to play
    </div>
  </div>
  <script>
    const c = document.getElementById("c"), ctx = c.getContext("2d");
    let py = 120, by = 120, bx = 260, ballY = 160, vx = 4, vy = 3, s1 = 0, s2 = 0;
    c.addEventListener("mousemove", e => {
      const r = c.getBoundingClientRect();
      py = Math.max(0, Math.min(240, e.clientY - r.top - 40));
    });
    window.addEventListener("keydown", e => {
      if (e.key === "ArrowUp") py = Math.max(0, py - 24);
      if (e.key === "ArrowDown") py = Math.min(240, py + 24);
    });
    function loop() {
      bx += vx; ballY += vy;
      if (ballY < 8 || ballY > 312) vy = -vy;
      by += Math.sign(ballY - (by + 40)) * 3.1;
      if (bx < 22 && ballY > py && ballY < py + 80) vx = Math.abs(vx) + 0.15;
      if (bx > 498 && ballY > by && ballY < by + 80) vx = -Math.abs(vx) - 0.15;
      if (bx < 0) {
        s2++; document.getElementById("p2").textContent = s2;
        bx = 260; ballY = 160; vx = 4;
      }
      if (bx > 520) {
        s1++; document.getElementById("p1").textContent = s1;
        bx = 260; ballY = 160; vx = -4;
      }
      ctx.fillStyle = "#090d13"; ctx.fillRect(0, 0, 520, 320);
      ctx.fillStyle = "#58a6ff"; ctx.fillRect(10, py, 10, 80);
      ctx.fillStyle = "#ff7b72"; ctx.fillRect(500, by, 10, 80);
      ctx.fillStyle = "#fff"; ctx.beginPath(); ctx.arc(bx, ballY, 7, 0, Math.PI * 2); ctx.fill();
      requestAnimationFrame(loop);
    }
    loop();
  </script>
</body>
</html>
"""
