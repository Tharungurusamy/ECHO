"""Selective Episodic & Semantic extraction, deduplication & conflict resolution (`H3`)."""

from __future__ import annotations

import re
from collections.abc import Sequence
from dataclasses import dataclass, field
from datetime import datetime
from difflib import SequenceMatcher

from pydantic import BaseModel, Field

from echo_core.cognitive.router import ModelTierRouter
from echo_core.cognitive.types import ChatMessage, ChatRole, LLMRequestConfig, ModelTier
from echo_core.memory.repository import MemoryRepository
from echo_core.memory.types import EpisodicMemoryRecord, SemanticMemoryRecord, SessionTurnRecord

_WORD_RE = re.compile(r"[a-z0-9]+")
_SENSITIVE_PATTERNS = (
    re.compile(r"sk-[A-Za-z0-9_\-]{8,}"),
    re.compile(r"AIza[A-Za-z0-9_\-]{8,}"),
    re.compile(r"(?i)\bbearer\s+[A-Za-z0-9._\-]{8,}"),
    re.compile(r"(?i)(?:api[_-]?key|password|passwd|secret|token)\s*[=:]\s*\S+"),
)
_TRIVIAL_PHRASES = frozenset(
    {
        "hi",
        "hello",
        "hey",
        "yo",
        "hiya",
        "howdy",
        "morning",
        "good morning",
        "good afternoon",
        "good evening",
        "good night",
        "gn",
        "gm",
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
        "sure",
        "yes",
        "no",
        "yep",
        "nope",
        "nah",
        "bye",
        "goodbye",
        "see ya",
        "lol",
        "haha",
        "hmm",
        "how are you",
        "whats up",
        "what s up",
    }
)


def _normalize_text(text: str) -> str:
    tokens = _WORD_RE.findall(text.lower())
    return " ".join(tokens)


def _token_set(text: str) -> set[str]:
    return set(_WORD_RE.findall(text.lower()))


def _combined_similarity(a: str, b: str) -> float:
    norm_a = _normalize_text(a)
    norm_b = _normalize_text(b)
    if not norm_a or not norm_b:
        return 0.0
    if norm_a == norm_b:
        return 1.0
    seq_ratio = SequenceMatcher(None, norm_a, norm_b).ratio()
    tokens_a = set(norm_a.split())
    tokens_b = set(norm_b.split())
    union = tokens_a | tokens_b
    jaccard = (len(tokens_a & tokens_b) / len(union)) if union else 0.0
    return (0.55 * seq_ratio) + (0.45 * jaccard)


def _token_overlap_ratio(a: str, b: str) -> float:
    tokens_a = _token_set(a)
    tokens_b = _token_set(b)
    union = tokens_a | tokens_b
    if not union:
        return 0.0
    return len(tokens_a & tokens_b) / len(union)


def _contains_sensitive_secret(text: str) -> bool:
    return any(pattern.search(text) is not None for pattern in _SENSITIVE_PATTERNS)


def is_trivially_non_salient(messages: Sequence[ChatMessage]) -> bool:
    """Return True when all user turns are pure greetings/acknowledgements without substance."""
    user_texts = [
        msg.content.strip()
        for msg in messages
        if msg.role is ChatRole.USER and msg.content.strip()
    ]
    if not user_texts:
        return True

    for raw in user_texts:
        normalized = _normalize_text(raw)
        if not normalized or normalized in _TRIVIAL_PHRASES:
            continue
        tokens = normalized.split()
        non_trivial = [tok for tok in tokens if tok not in _TRIVIAL_PHRASES]
        if not non_trivial:
            continue
        if len(tokens) >= 3 and len(non_trivial) >= 2:
            return False
        if len(" ".join(non_trivial)) >= 12:
            return False
    return True


class ExtractedEpisodicCandidate(BaseModel):
    """Structured episodic summary candidate produced by fast-tier extraction."""

    summary: str = Field(min_length=1)
    context_tags: list[str] = Field(default_factory=list)
    confidence: float = Field(default=0.7, ge=0.0, le=1.0)
    importance: float = Field(default=0.5, ge=0.0, le=1.0)


class ExtractedSemanticCandidate(BaseModel):
    """Structured semantic fact candidate produced by fast-tier extraction."""

    subject: str = Field(min_length=1)
    fact: str = Field(min_length=1)
    category: str = Field(default="general", min_length=1)
    confidence: float = Field(default=0.8, ge=0.0, le=1.0)
    importance: float = Field(default=0.6, ge=0.0, le=1.0)
    contradicts_id: int | None = None


class MemoryExtractionBatch(BaseModel):
    """Validated JSON response returned by `ModelTierRouter.generate_structured`."""

    episodic: list[ExtractedEpisodicCandidate] = Field(default_factory=list)
    semantic: list[ExtractedSemanticCandidate] = Field(default_factory=list)


@dataclass(frozen=True, slots=True)
class ExtractionConfig:
    """Threshold and policy settings governing selective `MemoryExtractor` filtering."""

    min_semantic_importance: float = 0.45
    min_semantic_confidence: float = 0.55
    min_episodic_importance: float = 0.50
    min_episodic_confidence: float = 0.55
    semantic_dedup_threshold: float = 0.82
    episodic_dedup_threshold: float = 0.80
    semantic_conflict_stem_threshold: float = 0.40
    allow_supersede_pinned: bool = False
    max_existing_context_items: int = 25


@dataclass(frozen=True, slots=True)
class MemoryExtractionReport:
    """Auditable outcome summary returned by `MemoryExtractor.extract_from_messages`."""

    skipped_trivial: bool = False
    created_episodic_ids: tuple[int, ...] = ()
    created_semantic_ids: tuple[int, ...] = ()
    deduplicated_episodic_ids: tuple[int, ...] = ()
    deduplicated_semantic_ids: tuple[int, ...] = ()
    superseded_semantic_pairs: tuple[tuple[int, int], ...] = ()
    rejected_low_salience: int = 0
    rejected_sensitive: int = 0
    notes: tuple[str, ...] = field(default_factory=tuple)


class MemoryExtractor:
    """Selectively extracts, deduplicates & reconciles episodic and semantic memories (`H3`)."""

    def __init__(
        self,
        repository: MemoryRepository,
        router: ModelTierRouter | None = None,
        *,
        config: ExtractionConfig | None = None,
    ) -> None:
        self.repository = repository
        self.router = router
        self.config = config or ExtractionConfig()

    async def extract_from_messages(
        self,
        messages: Sequence[ChatMessage],
        *,
        pre_extracted: MemoryExtractionBatch | None = None,
        now: datetime | str | None = None,
    ) -> MemoryExtractionReport:
        """Extract salient facts/episodes, deduplicate repeats, and supersede contradictions."""
        if is_trivially_non_salient(messages):
            return MemoryExtractionReport(skipped_trivial=True)

        if pre_extracted is not None:
            batch = pre_extracted
        else:
            if self.router is None:
                return MemoryExtractionReport(notes=("router_unavailable",))
            health = await self.router.health(verify_network=False)
            if health.requires_api_key and not health.has_api_key:
                return MemoryExtractionReport(notes=("cognitive_unconfigured",))
            batch = await self._run_llm_extraction(messages)

        return self.apply_batch(batch, now=now)

    async def extract_from_session_turns(
        self,
        turns: Sequence[SessionTurnRecord],
        *,
        pre_extracted: MemoryExtractionBatch | None = None,
        now: datetime | str | None = None,
    ) -> MemoryExtractionReport:
        """Convenience wrapper converting persisted `SessionTurnRecord` rows to `ChatMessage`."""
        messages = [
            ChatMessage(role=ChatRole(turn.role), content=turn.content)
            for turn in turns
        ]
        return await self.extract_from_messages(messages, pre_extracted=pre_extracted, now=now)

    def apply_batch(
        self,
        batch: MemoryExtractionBatch,
        *,
        now: datetime | str | None = None,
    ) -> MemoryExtractionReport:
        """Deterministically filter, deduplicate, and supersede a structured extraction batch."""
        created_epi: list[int] = []
        dedup_epi: list[int] = []
        created_sem: list[int] = []
        dedup_sem: list[int] = []
        superseded_pairs: list[tuple[int, int]] = []
        rejected_low = 0
        rejected_sensitive = 0

        active_episodic = list(self.repository.list_active_episodic(limit=200, now=now))
        for candidate in batch.episodic:
            if _contains_sensitive_secret(candidate.summary):
                rejected_sensitive += 1
                continue
            if (
                candidate.importance < self.config.min_episodic_importance
                or candidate.confidence < self.config.min_episodic_confidence
                or _normalize_text(candidate.summary) in _TRIVIAL_PHRASES
            ):
                rejected_low += 1
                continue

            dup = self._find_episodic_duplicate(candidate, active_episodic)
            if dup is not None:
                boosted_conf = min(1.0, max(dup.confidence, candidate.confidence) + 0.05)
                updated = self.repository.update_record(
                    "episodic",
                    dup.id,
                    fields={
                        "confidence": boosted_conf,
                        "importance": max(dup.importance, candidate.importance),
                    },
                    now=now,
                )
                if isinstance(updated, EpisodicMemoryRecord):
                    active_episodic = [
                        updated if item.id == updated.id else item for item in active_episodic
                    ]
                dedup_epi.append(dup.id)
                continue

            created = self.repository.create_episodic(
                summary=candidate.summary,
                context_tags=candidate.context_tags,
                source="cognitive_extraction",
                confidence=candidate.confidence,
                importance=candidate.importance,
                now=now,
            )
            active_episodic.append(created)
            created_epi.append(created.id)

        active_semantic = list(self.repository.list_active_semantic(limit=300, now=now))
        for candidate in batch.semantic:
            if (
                _contains_sensitive_secret(candidate.subject)
                or _contains_sensitive_secret(candidate.fact)
            ):
                rejected_sensitive += 1
                continue
            if (
                candidate.importance < self.config.min_semantic_importance
                or candidate.confidence < self.config.min_semantic_confidence
                or _normalize_text(candidate.fact) in _TRIVIAL_PHRASES
            ):
                rejected_low += 1
                continue

            dup = self._find_semantic_duplicate(candidate, active_semantic)
            if dup is not None:
                boosted_conf = min(1.0, max(dup.confidence, candidate.confidence) + 0.05)
                updated = self.repository.update_record(
                    "semantic",
                    dup.id,
                    fields={
                        "confidence": boosted_conf,
                        "importance": max(dup.importance, candidate.importance),
                    },
                    now=now,
                )
                if isinstance(updated, SemanticMemoryRecord):
                    active_semantic = [
                        updated if item.id == updated.id else item for item in active_semantic
                    ]
                dedup_sem.append(dup.id)
                continue

            contradicted = self._find_contradicted_semantic(candidate, active_semantic)
            created = self.repository.create_semantic(
                subject=candidate.subject,
                fact=candidate.fact,
                category=candidate.category,
                source="cognitive_extraction",
                confidence=candidate.confidence,
                importance=candidate.importance,
                now=now,
            )
            created_sem.append(created.id)
            active_semantic.append(created)

            remaining_active: list[SemanticMemoryRecord] = []
            for item in active_semantic:
                if item.id in contradicted:
                    self.repository.supersede_memory(
                        "semantic", old_id=item.id, new_id=created.id
                    )
                    superseded_pairs.append((item.id, created.id))
                else:
                    remaining_active.append(item)
            active_semantic = remaining_active

        return MemoryExtractionReport(
            skipped_trivial=False,
            created_episodic_ids=tuple(created_epi),
            created_semantic_ids=tuple(created_sem),
            deduplicated_episodic_ids=tuple(dedup_epi),
            deduplicated_semantic_ids=tuple(dedup_sem),
            superseded_semantic_pairs=tuple(superseded_pairs),
            rejected_low_salience=rejected_low,
            rejected_sensitive=rejected_sensitive,
        )

    async def _run_llm_extraction(
        self,
        messages: Sequence[ChatMessage],
    ) -> MemoryExtractionBatch:
        assert self.router is not None
        existing_semantic = self.repository.list_active_semantic(
            limit=self.config.max_existing_context_items
        )
        existing_lines = [
            f"- id={row.id} [{row.category}] {row.subject}: {row.fact}"
            for row in existing_semantic
        ]
        existing_block = "\n".join(existing_lines) if existing_lines else "(none)"

        transcript_lines = [
            f"{msg.role.value.upper()}: {msg.content.strip()}"
            for msg in messages
            if msg.role is not ChatRole.SYSTEM and msg.content.strip()
        ]
        system_prompt = (
            "Extract ONLY durable personal/project semantic facts and meaningful episodic events "
            "from the conversation. Ignore casual greetings, chit-chat, and generic "
            "acknowledgements by returning empty arrays. Never output secrets or passwords. "
            "If a new semantic fact directly contradicts an existing fact below, set "
            "`contradicts_id` to that existing row's numeric id.\n\n"
            f"Existing semantic facts:\n{existing_block}"
        )
        extraction_messages = [
            ChatMessage(role=ChatRole.SYSTEM, content=system_prompt),
            ChatMessage(role=ChatRole.USER, content="\n".join(transcript_lines)),
        ]
        return await self.router.generate_structured(
            extraction_messages,
            MemoryExtractionBatch,
            config=LLMRequestConfig(tier=ModelTier.FAST, temperature=0.1),
        )

    def _find_episodic_duplicate(
        self,
        candidate: ExtractedEpisodicCandidate,
        active_rows: Sequence[EpisodicMemoryRecord],
    ) -> EpisodicMemoryRecord | None:
        best_match: EpisodicMemoryRecord | None = None
        best_score = 0.0
        for row in active_rows:
            score = _combined_similarity(row.summary, candidate.summary)
            if score >= self.config.episodic_dedup_threshold and score > best_score:
                best_match = row
                best_score = score
        return best_match

    def _find_semantic_duplicate(
        self,
        candidate: ExtractedSemanticCandidate,
        active_rows: Sequence[SemanticMemoryRecord],
    ) -> SemanticMemoryRecord | None:
        best_match: SemanticMemoryRecord | None = None
        best_score = 0.0
        for row in active_rows:
            subj_sim = _combined_similarity(row.subject, candidate.subject)
            fact_sim = _combined_similarity(row.fact, candidate.fact)
            if subj_sim >= 0.80 and fact_sim >= self.config.semantic_dedup_threshold:
                combined = (subj_sim + fact_sim) / 2.0
                if combined > best_score:
                    best_match = row
                    best_score = combined
        return best_match

    def _find_contradicted_semantic(
        self,
        candidate: ExtractedSemanticCandidate,
        active_rows: Sequence[SemanticMemoryRecord],
    ) -> set[int]:
        contradicted: set[int] = set()
        norm_subj = _normalize_text(candidate.subject)
        norm_cat = _normalize_text(candidate.category)

        for row in active_rows:
            if row.user_pinned and not self.config.allow_supersede_pinned:
                continue
            if candidate.contradicts_id is not None and row.id == candidate.contradicts_id:
                contradicted.add(row.id)
                continue
            if (
                _normalize_text(row.subject) == norm_subj
                and _normalize_text(row.category) == norm_cat
            ):
                stem_overlap = _token_overlap_ratio(row.fact, candidate.fact)
                if stem_overlap >= self.config.semantic_conflict_stem_threshold:
                    contradicted.add(row.id)
        return contradicted
