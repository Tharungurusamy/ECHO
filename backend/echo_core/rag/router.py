"""Lightweight cognitive RAG query router (`PHASE-I I4`).

Decides deterministically with zero external LLM calls whether an incoming
user turn warrants hybrid RAG retrieval vs purely conversational handling.
"""

from __future__ import annotations

import re
from dataclasses import dataclass
from typing import Literal

from echo_core.rag.dual_index import DualIndexStore

RagRoutingMode = Literal["auto", "always", "off"]

_PUNCT_STRIP_RE = re.compile(r"[^\w\s?]+", re.UNICODE)
_TOKEN_RE = re.compile(r"[0-9A-Za-z_]+")

_SOCIAL_OPENERS: frozenset[str] = frozenset(
    {
        "hi",
        "hello",
        "hey",
        "yo",
        "sup",
        "hola",
        "morning",
        "good morning",
        "good afternoon",
        "good evening",
        "good night",
        "thanks",
        "thank you",
        "thx",
        "ty",
        "ok",
        "okay",
        "k",
        "kk",
        "cool",
        "nice",
        "great",
        "awesome",
        "got it",
        "sounds good",
        "bye",
        "goodbye",
        "see ya",
        "see you",
        "how are you",
        "how is it going",
        "whats up",
        "what is up",
        "who are you",
    }
)


@dataclass(frozen=True, slots=True)
class RagRoutingDecision:
    """Deterministic routing outcome explaining whether RAG retrieval should execute."""

    should_use_rag: bool
    mode: RagRoutingMode
    reason: str


class RagQueryRouter:
    """Routes cognitive chat queries between grounded RAG retrieval and casual chat."""

    def __init__(self, dual_index: DualIndexStore) -> None:
        self._dual_index = dual_index

    def decide(
        self,
        query: str,
        *,
        mode: RagRoutingMode = "auto",
        collections: list[str] | tuple[str, ...] | None = None,
    ) -> RagRoutingDecision:
        """Return whether ``query`` should invoke `HybridRetriever`."""
        cleaned = query.strip()
        if mode == "off":
            return RagRoutingDecision(should_use_rag=False, mode=mode, reason="routing_off")
        if not cleaned:
            return RagRoutingDecision(should_use_rag=False, mode=mode, reason="empty_query")

        stats = self._dual_index.stats()
        if stats.chunk_count == 0:
            return RagRoutingDecision(should_use_rag=False, mode=mode, reason="empty_index")

        if collections:
            requested = {c.strip() for c in collections if c.strip()}
            if requested and not (requested & set(stats.collections)):
                return RagRoutingDecision(
                    should_use_rag=False,
                    mode=mode,
                    reason="matching_collection_empty",
                )

        if mode == "always":
            return RagRoutingDecision(should_use_rag=True, mode=mode, reason="forced_always")

        normalized = _PUNCT_STRIP_RE.sub(" ", cleaned.lower()).replace("?", "").strip()
        normalized_spaces = " ".join(normalized.split())
        if normalized_spaces in _SOCIAL_OPENERS:
            return RagRoutingDecision(
                should_use_rag=False,
                mode=mode,
                reason="conversational_turn",
            )

        tokens = _TOKEN_RE.findall(normalized_spaces)
        if len(tokens) == 1 and len(tokens[0]) <= 2:
            return RagRoutingDecision(
                should_use_rag=False,
                mode=mode,
                reason="short_interjection",
            )

        return RagRoutingDecision(should_use_rag=True, mode=mode, reason="knowledge_query")


__all__ = [
    "RagQueryRouter",
    "RagRoutingDecision",
    "RagRoutingMode",
]
