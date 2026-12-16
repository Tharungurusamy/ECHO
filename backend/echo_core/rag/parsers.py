"""Deterministic document parsers for Markdown, plain text, and PDF (`PHASE-I I1`)."""

from __future__ import annotations

import codecs
import re
import zlib
from pathlib import Path

from echo_core.rag.normalizer import decode_utf8_bytes, normalize_text
from echo_core.rag.types import MediaType, ParsedBlock, ParsedDocument, RagParseError

SUPPORTED_EXTENSIONS: dict[str, MediaType] = {
    ".md": "markdown",
    ".markdown": "markdown",
    ".txt": "text",
    ".pdf": "pdf",
}

_MD_HEADING_RE = re.compile(r"^(#{1,6})\s+(.+?)\s*#*\s*$")
_FENCE_RE = re.compile(r"^```|^~~~")
_PDF_OBJ_RE = re.compile(rb"(\d+)\s+(\d+)\s+obj\b(.*?)\bendobj\b", re.DOTALL)
_PDF_STREAM_RE = re.compile(rb"stream\r?\n(.*?)\r?\n?endstream", re.DOTALL)
_PDF_PAGE_TYPE_RE = re.compile(rb"/Type\s*/Page(?![a-zA-Z])")
_PDF_PAGES_TYPE_RE = re.compile(rb"/Type\s*/Pages(?![a-zA-Z])")
_PDF_KIDS_RE = re.compile(rb"/Kids\s*\[(.*?)\]", re.DOTALL)
_PDF_REF_RE = re.compile(rb"(\d+)\s+\d+\s+R")
_PDF_CONTENTS_ARRAY_RE = re.compile(rb"/Contents\s*\[(.*?)\]", re.DOTALL)
_PDF_CONTENTS_SINGLE_RE = re.compile(rb"/Contents\s+(\d+)\s+\d+\s+R")
_PDF_ROOT_RE = re.compile(rb"/Root\s+(\d+)\s+\d+\s+R")
_PDF_PAGES_REF_RE = re.compile(rb"/Pages\s+(\d+)\s+\d+\s+R")
_PDF_HEX_HEADING_MAX_LEN = 72


def media_type_for_path(path: Path) -> MediaType:
    """Resolve canonical `MediaType` from file extension or raise `RagParseError`."""
    ext = path.suffix.lower()
    mtype = SUPPORTED_EXTENSIONS.get(ext)
    if mtype is None:
        raise RagParseError(f"Unsupported RAG document extension: {ext or '(none)'}")
    return mtype


def parse_markdown(raw_bytes: bytes, path: Path) -> ParsedDocument:
    """Parse UTF-8 Markdown preserving hierarchical `#` headings and ignoring code fences."""
    text = decode_utf8_bytes(raw_bytes, source_name=path.name)
    text = text.replace("\r\n", "\n").replace("\r", "\n")

    heading_stack: list[tuple[int, str]] = []
    current_lines: list[str] = []
    blocks: list[ParsedBlock] = []
    char_cursor = 0
    in_fence = False
    doc_title = path.stem

    def _flush(section_label: str) -> None:
        nonlocal char_cursor
        raw_section = "\n".join(current_lines)
        current_lines.clear()
        cleaned = normalize_text(raw_section)
        if not cleaned:
            return
        start = char_cursor
        end = start + len(cleaned)
        char_cursor = end + 2
        blocks.append(
            ParsedBlock(
                section=section_label,
                page_number=None,
                text=cleaned,
                char_start=start,
                char_end=end,
            )
        )

    def _current_section() -> str:
        if not heading_stack:
            return doc_title
        return " > ".join(title for _, title in heading_stack)

    for line in text.split("\n"):
        stripped = line.strip()
        if _FENCE_RE.match(stripped):
            in_fence = not in_fence
            current_lines.append(line)
            continue

        if not in_fence:
            match = _MD_HEADING_RE.match(stripped)
            if match:
                _flush(_current_section())
                level = len(match.group(1))
                title = normalize_text(match.group(2)) or doc_title
                while heading_stack and heading_stack[-1][0] >= level:
                    heading_stack.pop()
                heading_stack.append((level, title))
                if level == 1 and doc_title == path.stem:
                    doc_title = title
                continue

        current_lines.append(line)

    _flush(_current_section())
    return ParsedDocument(
        path=path,
        media_type="markdown",
        title=doc_title,
        blocks=tuple(blocks),
        total_pages=None,
    )


def parse_plain_text(raw_bytes: bytes, path: Path) -> ParsedDocument:
    """Parse UTF-8 plain text into normalized paragraph blocks."""
    raw = decode_utf8_bytes(raw_bytes, source_name=path.name)
    normalized = normalize_text(raw)
    if not normalized:
        return ParsedDocument(
            path=path,
            media_type="text",
            title=path.stem,
            blocks=(),
            total_pages=None,
        )

    blocks: list[ParsedBlock] = []
    cursor = 0
    for para in normalized.split("\n\n"):
        cleaned = para.strip()
        if not cleaned:
            continue
        start = cursor
        end = start + len(cleaned)
        cursor = end + 2
        blocks.append(
            ParsedBlock(
                section=path.stem,
                page_number=None,
                text=cleaned,
                char_start=start,
                char_end=end,
            )
        )

    return ParsedDocument(
        path=path,
        media_type="text",
        title=path.stem,
        blocks=tuple(blocks),
        total_pages=None,
    )


def _decode_pdf_literal(raw: bytes) -> str:
    out = bytearray()
    idx = 0
    n = len(raw)
    escapes = {
        ord("n"): 10,
        ord("r"): 13,
        ord("t"): 9,
        ord("b"): 8,
        ord("f"): 12,
        ord("("): ord("("),
        ord(")"): ord(")"),
        ord("\\"): ord("\\"),
    }
    while idx < n:
        ch = raw[idx]
        if ch == ord("\\") and idx + 1 < n:
            nxt = raw[idx + 1]
            if nxt in escapes:
                out.append(escapes[nxt])
                idx += 2
                continue
            if nxt in (10, 13):
                idx += 2
                if nxt == 13 and idx < n and raw[idx] == 10:
                    idx += 1
                continue
            if ord("0") <= nxt <= ord("7"):
                oct_digits = bytes([nxt])
                idx += 2
                for _ in range(2):
                    if idx < n and ord("0") <= raw[idx] <= ord("7"):
                        oct_digits += bytes([raw[idx]])
                        idx += 1
                    else:
                        break
                out.append(int(oct_digits, 8) & 0xFF)
                continue
            out.append(nxt)
            idx += 2
            continue
        out.append(ch)
        idx += 1
    if out.startswith(codecs.BOM_UTF16_BE):
        return out[2:].decode("utf-16-be", errors="replace")
    return out.decode("latin-1", errors="replace")


def _decode_pdf_hex(raw_hex: bytes) -> str:
    cleaned = re.sub(rb"\s+", b"", raw_hex)
    if len(cleaned) % 2 == 1:
        cleaned += b"0"
    try:
        data = bytes.fromhex(cleaned.decode("ascii"))
    except ValueError:
        return ""
    if data.startswith(codecs.BOM_UTF16_BE):
        return data[2:].decode("utf-16-be", errors="replace")
    return data.decode("latin-1", errors="replace")


def _extract_pdf_text_from_content_stream(stream_bytes: bytes) -> str:
    """Extract readable lines from PDF `BT ... ET` text operators cleanly."""
    lines: list[str] = []
    current_tokens: list[str] = []
    n = len(stream_bytes)
    idx = 0

    def _flush_line() -> None:
        if current_tokens:
            joined = "".join(current_tokens).strip()
            if joined:
                lines.append(joined)
            current_tokens.clear()

    while idx < n:
        ch = stream_bytes[idx]
        if ch == ord("%"):
            while idx < n and stream_bytes[idx] not in (10, 13):
                idx += 1
            continue
        if ch == ord("("):
            idx += 1
            depth = 1
            buf = bytearray()
            while idx < n and depth > 0:
                cur = stream_bytes[idx]
                if cur == ord("\\") and idx + 1 < n:
                    buf.append(cur)
                    buf.append(stream_bytes[idx + 1])
                    idx += 2
                    continue
                if cur == ord("("):
                    depth += 1
                    buf.append(cur)
                elif cur == ord(")"):
                    depth -= 1
                    if depth > 0:
                        buf.append(cur)
                else:
                    buf.append(cur)
                idx += 1
            current_tokens.append(_decode_pdf_literal(bytes(buf)))
            continue
        if ch == ord("<") and not stream_bytes[idx : idx + 2] == b"<<":
            end = stream_bytes.find(b">", idx + 1)
            if end != -1:
                current_tokens.append(_decode_pdf_hex(stream_bytes[idx + 1 : end]))
                idx = end + 1
                continue
        if stream_bytes[idx : idx + 2] in (b"TD", b"Td", b"T*", b"ET"):
            _flush_line()
            idx += 2
            continue
        if ch == ord("'") or ch == ord('"'):
            _flush_line()
            idx += 1
            continue
        idx += 1

    _flush_line()
    return "\n".join(lines)


def _extract_stream_payload(obj_body: bytes) -> bytes | None:
    match = _PDF_STREAM_RE.search(obj_body)
    if match is None:
        return None
    raw_stream = match.group(1)
    if raw_stream.endswith(b"\r\n"):
        raw_stream = raw_stream[:-2]
    elif raw_stream.endswith(b"\n") or raw_stream.endswith(b"\r"):
        raw_stream = raw_stream[:-1]
    if b"/FlateDecode" in obj_body:
        try:
            return zlib.decompress(raw_stream)
        except zlib.error:
            return raw_stream
    return raw_stream


def _collect_pdf_objects(raw_bytes: bytes) -> dict[int, bytes]:
    objects: dict[int, bytes] = {}
    for match in _PDF_OBJ_RE.finditer(raw_bytes):
        obj_id = int(match.group(1))
        body = match.group(3)
        objects[obj_id] = body
        if b"/Type /ObjStm" in body or b"/Type/ObjStm" in body:
            decompressed = _extract_stream_payload(body)
            if decompressed:
                first_match = re.search(rb"/First\s+(\d+)", body)
                if first_match:
                    first_off = int(first_match.group(1))
                    header = decompressed[:first_off].decode("latin-1", errors="replace").split()
                    pairs: list[tuple[int, int]] = []
                    for i in range(0, len(header) - 1, 2):
                        try:
                            pairs.append((int(header[i]), int(header[i + 1])))
                        except ValueError:
                            break
                    for pos, (inner_id, offset) in enumerate(pairs):
                        start = first_off + offset
                        end = (
                            first_off + pairs[pos + 1][1]
                            if pos + 1 < len(pairs)
                            else len(decompressed)
                        )
                        objects[inner_id] = decompressed[start:end]
    return objects


def _extract_pdf_pages_pure(raw_bytes: bytes) -> list[str]:
    if not raw_bytes.lstrip().startswith(b"%PDF-"):
        raise RagParseError("File does not start with valid %PDF- header")
    if b"/Encrypt" in raw_bytes[-4096:]:
        raise RagParseError("Encrypted PDF documents are not supported")

    objects = _collect_pdf_objects(raw_bytes)
    if not objects:
        raise RagParseError("No PDF objects found in document")

    page_obj_ids: list[int] = []

    def _walk_pages(node_id: int, visited: set[int]) -> None:
        if node_id in visited or node_id not in objects:
            return
        visited.add(node_id)
        body = objects[node_id]
        if _PDF_PAGES_TYPE_RE.search(body):
            kids_match = _PDF_KIDS_RE.search(body)
            if kids_match:
                for ref in _PDF_REF_RE.finditer(kids_match.group(1)):
                    _walk_pages(int(ref.group(1)), visited)
        elif _PDF_PAGE_TYPE_RE.search(body):
            page_obj_ids.append(node_id)

    root_id: int | None = None
    root_match = _PDF_ROOT_RE.search(raw_bytes)
    if root_match:
        root_id = int(root_match.group(1))
    if root_id is not None and root_id in objects:
        pages_ref = _PDF_PAGES_REF_RE.search(objects[root_id])
        if pages_ref:
            _walk_pages(int(pages_ref.group(1)), set())

    if not page_obj_ids:
        for oid in sorted(objects):
            if _PDF_PAGE_TYPE_RE.search(objects[oid]):
                page_obj_ids.append(oid)

    pages_text: list[str] = []
    for page_id in page_obj_ids:
        body = objects[page_id]
        content_ids: list[int] = []
        arr_match = _PDF_CONTENTS_ARRAY_RE.search(body)
        if arr_match:
            content_ids = [int(m.group(1)) for m in _PDF_REF_RE.finditer(arr_match.group(1))]
        else:
            single_match = _PDF_CONTENTS_SINGLE_RE.search(body)
            if single_match:
                content_ids = [int(single_match.group(1))]

        chunks: list[str] = []
        for cid in content_ids:
            c_body = objects.get(cid)
            if c_body is None:
                continue
            payload = _extract_stream_payload(c_body)
            if payload:
                extracted = _extract_pdf_text_from_content_stream(payload)
                if extracted:
                    chunks.append(extracted)
        pages_text.append("\n".join(chunks))

    return pages_text


def _infer_pdf_section(page_text: str, page_number: int, fallback_title: str) -> str:
    for line in page_text.split("\n"):
        candidate = line.strip()
        if not candidate:
            continue
        if len(candidate) <= _PDF_HEX_HEADING_MAX_LEN and not candidate.endswith("."):
            return candidate
        break
    return f"{fallback_title} (p. {page_number})"


def parse_pdf(raw_bytes: bytes, path: Path) -> ParsedDocument:
    """Parse PDF bytes into per-page normalized `ParsedBlock` entries."""
    pages_raw: list[str] | None = None
    try:
        import pypdf  # type: ignore[import-not-found]
    except ImportError:
        pypdf = None

    if pypdf is not None:
        from io import BytesIO

        try:
            reader = pypdf.PdfReader(BytesIO(raw_bytes))
            if reader.is_encrypted:
                raise RagParseError(f"Encrypted PDF is not supported: {path.name}")
            pages_raw = [page.extract_text() or "" for page in reader.pages]
        except RagParseError:
            raise
        except Exception as exc:
            raise RagParseError(f"Failed to parse PDF {path.name}: {exc}") from exc
    else:
        pages_raw = _extract_pdf_pages_pure(raw_bytes)

    blocks: list[ParsedBlock] = []
    char_cursor = 0
    for idx, page_text in enumerate(pages_raw, start=1):
        cleaned = normalize_text(page_text)
        if not cleaned:
            continue
        section = _infer_pdf_section(cleaned, idx, path.stem)
        start = char_cursor
        end = start + len(cleaned)
        char_cursor = end + 2
        blocks.append(
            ParsedBlock(
                section=section,
                page_number=idx,
                text=cleaned,
                char_start=start,
                char_end=end,
            )
        )

    if not blocks:
        raise RagParseError(f"PDF contained no extractable text: {path.name}")

    return ParsedDocument(
        path=path,
        media_type="pdf",
        title=path.stem,
        blocks=tuple(blocks),
        total_pages=len(pages_raw),
    )


def parse_file(path: Path, raw_bytes: bytes | None = None) -> ParsedDocument:
    """Dispatch document parsing based on canonical file extension."""
    resolved = path.expanduser().resolve()
    mtype = media_type_for_path(resolved)
    payload = raw_bytes if raw_bytes is not None else resolved.read_bytes()
    if mtype == "markdown":
        return parse_markdown(payload, resolved)
    if mtype == "text":
        return parse_plain_text(payload, resolved)
    return parse_pdf(payload, resolved)
