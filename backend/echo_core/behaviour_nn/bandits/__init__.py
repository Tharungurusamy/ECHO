"""Contextual bandit training & counterfactual offline evaluation (`PHASE-O Milestone O2`)."""

from echo_core.behaviour_nn.bandits.evaluator import (
    BanditPolicyComparisonReport,
    CounterfactualMetrics,
    OfflinePolicyEvaluator,
    OfflinePolicyProbFn,
)
from echo_core.behaviour_nn.bandits.linucb import (
    BanditActionScore,
    DisjointLinUCBBandit,
    LinUCBConfig,
)
from echo_core.behaviour_nn.bandits.neural_ucb import (
    NeuralUCBBandit,
    NeuralUCBConfig,
)
from echo_core.behaviour_nn.bandits.shadow import (
    PolicyMode,
    PolicyRoutedScoreResult,
    ShadowComparisonRecord,
    ShadowComparisonSummary,
    ShadowPolicyScorer,
    build_default_audited_bandit,
)

__all__ = [
    "BanditActionScore",
    "BanditPolicyComparisonReport",
    "CounterfactualMetrics",
    "DisjointLinUCBBandit",
    "LinUCBConfig",
    "NeuralUCBBandit",
    "NeuralUCBConfig",
    "OfflinePolicyEvaluator",
    "OfflinePolicyProbFn",
    "PolicyMode",
    "PolicyRoutedScoreResult",
    "ShadowComparisonRecord",
    "ShadowComparisonSummary",
    "ShadowPolicyScorer",
    "build_default_audited_bandit",
]
