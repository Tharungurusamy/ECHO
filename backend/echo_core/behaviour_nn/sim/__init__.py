"""Desktop-behaviour simulator, reward specification & replay builder (`PHASE-O Milestone O1`)."""

from echo_core.behaviour_nn.sim.environment import (
    BaselineMLPPolicy,
    DesktopBehaviourSimulator,
    DesktopSimState,
    HeuristicBaselinePolicy,
    PolicyFn,
    ScenarioArchetype,
    SimulatedStep,
    SimulationEpisode,
    SimulationMetrics,
    feasible_actions_for_state,
)
from echo_core.behaviour_nn.sim.replay import (
    ReplayDataset,
    ReplayDatasetBuilder,
    ReplayDatasetSummary,
    ReplaySource,
    ReplayTransition,
    load_replay_jsonl,
    save_replay_jsonl,
)
from echo_core.behaviour_nn.sim.reward import (
    ACTIVE_INTRUSIVE_ACTIONS,
    CALM_RESTRAINT_ACTIONS,
    RewardBreakdown,
    RewardFunction,
    RewardObservation,
    RewardWeights,
)

__all__ = [
    "ACTIVE_INTRUSIVE_ACTIONS",
    "CALM_RESTRAINT_ACTIONS",
    "BaselineMLPPolicy",
    "DesktopBehaviourSimulator",
    "DesktopSimState",
    "HeuristicBaselinePolicy",
    "PolicyFn",
    "ReplayDataset",
    "ReplayDatasetBuilder",
    "ReplayDatasetSummary",
    "ReplaySource",
    "ReplayTransition",
    "RewardBreakdown",
    "RewardFunction",
    "RewardObservation",
    "RewardWeights",
    "ScenarioArchetype",
    "SimulatedStep",
    "SimulationEpisode",
    "SimulationMetrics",
    "feasible_actions_for_state",
    "load_replay_jsonl",
    "save_replay_jsonl",
]
