"""ECHO Memory Engine domain models, SQLite repository & memory services (`PHASE-H`)."""

from echo_core.memory.extractor import (
    ExtractedEpisodicCandidate,
    ExtractedSemanticCandidate,
    ExtractionConfig,
    MemoryExtractionBatch,
    MemoryExtractionReport,
    MemoryExtractor,
    is_trivially_non_salient,
)
from echo_core.memory.preferences import PreferenceMemory
from echo_core.memory.procedural import ProceduralMemory
from echo_core.memory.recall import MemoryRecallEngine, RecalledMemoryItem, RecallWeights
from echo_core.memory.repository import UNSET, MemoryRepository
from echo_core.memory.short_term import ShortTermMemory
from echo_core.memory.types import (
    EpisodicMemoryRecord,
    ExpirationSweepReport,
    MemorySearchHit,
    MemoryType,
    PreferenceMemoryRecord,
    ProceduralMemoryRecord,
    SemanticMemoryRecord,
    SessionTurnRecord,
    TurnRole,
)

__all__ = [
    "UNSET",
    "EpisodicMemoryRecord",
    "ExpirationSweepReport",
    "ExtractedEpisodicCandidate",
    "ExtractedSemanticCandidate",
    "ExtractionConfig",
    "MemoryExtractionBatch",
    "MemoryExtractionReport",
    "MemoryExtractor",
    "MemoryRecallEngine",
    "MemoryRepository",
    "MemorySearchHit",
    "MemoryType",
    "PreferenceMemory",
    "PreferenceMemoryRecord",
    "ProceduralMemory",
    "ProceduralMemoryRecord",
    "RecallWeights",
    "RecalledMemoryItem",
    "SemanticMemoryRecord",
    "SessionTurnRecord",
    "ShortTermMemory",
    "TurnRole",
    "is_trivially_non_salient",
]
