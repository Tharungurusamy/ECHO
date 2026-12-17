"""Stage DL-3 Fast Neural Intent, Tool & Slot Router (`<5 ms` CPU inference)."""

from echo_core.routing.bundle import (
    RouterBundleManifest,
    load_verified_router_bundle,
    resolve_default_router_bundle_dir,
    save_router_bundle,
)
from echo_core.routing.corpus import (
    FILE_TYPE_LABELS,
    INTENT_LABELS,
    ROOT_HINT_LABELS,
    RouterCorpusBundle,
    RouterUtteranceSample,
    build_intent_router_corpus,
)
from echo_core.routing.model import (
    INTENT_STRUCTURAL_DIMS,
    NeuralIntentRouterNet,
    encode_context_and_utterance,
    extract_structural_features,
)
from echo_core.routing.service import (
    BaselineRouterBenchmark,
    NeuralRouteClassification,
    NeuralRouterService,
    classify_heuristic_baseline,
)
from echo_core.routing.slots import (
    ExtractedToolCandidate,
    extract_tool_slots,
)

__all__ = [
    "BaselineRouterBenchmark",
    "ExtractedToolCandidate",
    "FILE_TYPE_LABELS",
    "INTENT_LABELS",
    "INTENT_STRUCTURAL_DIMS",
    "NeuralIntentRouterNet",
    "NeuralRouteClassification",
    "NeuralRouterService",
    "ROOT_HINT_LABELS",
    "RouterBundleManifest",
    "RouterCorpusBundle",
    "RouterUtteranceSample",
    "build_intent_router_corpus",
    "classify_heuristic_baseline",
    "encode_context_and_utterance",
    "extract_structural_features",
    "extract_tool_slots",
    "load_verified_router_bundle",
    "resolve_default_router_bundle_dir",
    "save_router_bundle",
]
