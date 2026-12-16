"""Core risk-tier taxonomy and shared constants for agent tools (`PHASE-N N1`)."""

from __future__ import annotations

from enum import IntEnum


class RiskTier(IntEnum):
    """Mandatory risk classification governing every registered ECHO tool."""

    READ_ONLY = 0
    REVERSIBLE_LOCAL = 1
    DESTRUCTIVE_EXTERNAL = 2
    GUI_AUTOMATION = 3

    @property
    def label(self) -> str:
        labels = {
            RiskTier.READ_ONLY: "ReadOnly",
            RiskTier.REVERSIBLE_LOCAL: "ReversibleLocal",
            RiskTier.DESTRUCTIVE_EXTERNAL: "Destructive/External",
            RiskTier.GUI_AUTOMATION: "GUIAutomation",
        }
        return labels[self]

    @property
    def requires_approval(self) -> bool:
        """Tier 2 and Tier 3 operations always require explicit human approval."""
        return self >= RiskTier.DESTRUCTIVE_EXTERNAL
