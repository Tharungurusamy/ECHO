"""UTF-8 cleanup, Unicode NFC normalization, and token estimation for RAG (`PHASE-I I1`)."""

from __future__ import annotations

import hashlib
import re
import unicodedata

from echo_core.rag.types import RagParseError

_MULTI_SPACE_RE = re.compile(r"[ \t\u00a0\u200b]+")
_MULTI_NEWLINE_RE = re.compile(r"\n{3,}")


def decode_utf8_bytes(raw_bytes: bytes, *, source_name: str = "document") -> str:
    """Decode UTF-8 (stripping BOM) or raise `RagParseError` on binary/non-text data."""
    if b"\x00" in raw_bytes:
        raise RagParseError(f"{source_name} contains NUL bytes and cannot be decoded as text")
    text = raw_bytes.decode("utf-8-sig", errors="strict")
    return text


def normalize_text(text: str) -> str:
    """Apply Unicode NFC cleanup, control-char stripping, and clean whitespace collapsing."""
    nfc = unicodedata.normalize("NFC", text)
    unified_newlines = nfc.replace("\r\n", "\n").replace("\r", "\n")

    cleaned_chars: list[str] = []
    for ch in unified_newlines:
        if ch in ("\n", "\t"):
            cleaned_chars.append(ch)
        elif unicodedata.category(ch) == "Cc":
            # Drop C0/C1 control characters other than newline/tab.
            continue
        else:
            cleaned_chars.append(ch)

    raw_lines = "".join(cleaned_chars).split("\n")
    normalized_lines = [_MULTI_SPACE_RE.sub(" ", line).strip() for line in raw_lines]
    joined = "\n".join(normalized_lines)
    return _MULTI_NEWLINE_RE.sub("\n\n", joined).strip()


def estimate_rag_tokens(text: str) -> int:
    """Deterministic ~4 chars/token estimator aligned with `PromptAssembler` budgeting."""
    stripped = text.strip()
    if not stripped:
        return 0
    return max(1, (len(stripped) + 3) // 4)


def compute_sha256_bytes(data: bytes) -> str:
    """Compute lowercase hexadecimal SHA-256 digest of raw bytes."""
    return hashlib.sha256(data).hexdigest()


def compute_sha256_text(text: str) -> str:
    """Compute lowercase hexadecimal SHA-256 digest of normalized UTF-8 text."""
    return hashlib.sha256(text.encode("utf-8")).hexdigest()
