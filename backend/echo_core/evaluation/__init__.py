"""Stage DL-4 unified offline Deep Learning evaluation bench across DL-1..DL-3."""

from __future__ import annotations

from typing import TYPE_CHECKING, Any

if TYPE_CHECKING:
    from echo_core.evaluation.dl_bench import (
        BehaviourBenchMetrics,
        DLBenchReport,
        IntentRouterBenchMetrics,
        RagBenchMetrics,
        run_deep_learning_bench,
    )

__all__ = [
    "BehaviourBenchMetrics",
    "DLBenchReport",
    "IntentRouterBenchMetrics",
    "RagBenchMetrics",
    "run_deep_learning_bench",
]


def __getattr__(name: str) -> Any:
    if name in __all__:
        from echo_core.evaluation import dl_bench

        return getattr(dl_bench, name)
    raise AttributeError(f"module {__name__!r} has no attribute {name!r}")
