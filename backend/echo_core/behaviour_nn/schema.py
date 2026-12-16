"""Canonical Swift <-> Python v1 behaviour feature contract (`PHASE-E Milestone E1`)."""

from __future__ import annotations

import hashlib
import json
from enum import StrEnum
from pathlib import Path

from pydantic import BaseModel, Field, model_validator

BEHAVIOUR_CLASSES_V1: tuple[str, ...] = (
    "idle",
    "look_around",
    "wander",
    "sit",
    "sleep",
    "greet",
    "listen",
    "think",
    "talk",
    "work_focus",
)

CONTEXT_CATEGORIES_V1: tuple[str, ...] = (
    "unknown",
    "development",
    "communication",
    "browser",
    "creative",
    "productivity",
    "media",
    "other",
)

ACTIVITY_STATES_V1: tuple[str, ...] = (
    "active",
    "idle",
    "away",
    "locked",
    "sleeping",
    "unknown",
)


class FeatureKind(StrEnum):
    CONTINUOUS = "continuous"
    BINARY = "binary"
    ONEHOT = "onehot"


class FeatureSpec(BaseModel):
    index: int = Field(ge=0)
    name: str = Field(min_length=1)
    group: str = Field(min_length=1)
    kind: FeatureKind
    min_value: float = 0.0
    max_value: float = 1.0

    @model_validator(mode="after")
    def _validate_bounds(self) -> FeatureSpec:
        if self.min_value > self.max_value:
            raise ValueError(f"Feature {self.name!r} has min_value > max_value")
        return self


class FeatureSchema(BaseModel):
    schema_version: int = Field(ge=1)
    schema_hash: str = Field(min_length=64, max_length=64)
    behaviour_classes: list[str]
    features: list[FeatureSpec]

    @property
    def num_features(self) -> int:
        return len(self.features)

    @property
    def num_classes(self) -> int:
        return len(self.behaviour_classes)

    def class_index(self, label: str) -> int:
        return self.behaviour_classes.index(label)

    def feature_index_map(self) -> dict[str, int]:
        return {spec.name: spec.index for spec in self.features}

    def canonical_representation(self) -> str:
        """Exact canonical digest format mirrored in `EchoBehaviour/FeatureSchema.swift`."""
        lines = [
            f"schema_version={self.schema_version}",
            f"classes={','.join(self.behaviour_classes)}",
        ]
        for spec in sorted(self.features, key=lambda item: item.index):
            lines.append(
                f"feature={spec.index}:{spec.name}:{spec.group}:{spec.kind.value}:"
                f"{spec.min_value:.6f}:{spec.max_value:.6f}"
            )
        return "\n".join(lines)

    def compute_canonical_hash(self) -> str:
        return hashlib.sha256(self.canonical_representation().encode("utf-8")).hexdigest()

    @model_validator(mode="after")
    def _validate_integrity(self) -> FeatureSchema:
        if tuple(self.behaviour_classes) != BEHAVIOUR_CLASSES_V1:
            raise ValueError("behaviour_classes does not match canonical v1 taxonomy")
        ordered = sorted(self.features, key=lambda item: item.index)
        if len(ordered) != 32:
            raise ValueError(f"Expected 32 v1 features, got {len(ordered)}")
        seen_names: set[str] = set()
        for expected_idx, spec in enumerate(ordered):
            if spec.index != expected_idx:
                raise ValueError(f"Non-contiguous feature index at {expected_idx}: {spec.index}")
            if spec.name in seen_names:
                raise ValueError(f"Duplicate feature name: {spec.name}")
            seen_names.add(spec.name)
        computed = self.compute_canonical_hash()
        if self.schema_hash != computed:
            raise ValueError(
                f"Feature schema hash mismatch: file={self.schema_hash} != computed={computed}"
            )
        return self

    @classmethod
    def load_from_file(cls, path: Path) -> FeatureSchema:
        raw = json.loads(path.read_text(encoding="utf-8"))
        return cls.model_validate(raw)

    @classmethod
    def load_default(cls) -> FeatureSchema:
        default_path = resolve_default_schema_path()
        if default_path.is_file():
            return cls.load_from_file(default_path)
        return canonical_v1_schema()


def _build_v1_specs() -> list[FeatureSpec]:
    raw_specs: list[tuple[str, str, FeatureKind]] = [
        ("internal_energy", "internal_state", FeatureKind.CONTINUOUS),
        ("internal_engagement", "internal_state", FeatureKind.CONTINUOUS),
        ("internal_curiosity", "internal_state", FeatureKind.CONTINUOUS),
        ("typing_recency_norm", "activity", FeatureKind.CONTINUOUS),
        ("away_duration_norm", "activity", FeatureKind.CONTINUOUS),
        ("wander_multiplier_norm", "policy", FeatureKind.CONTINUOUS),
        ("idle_multiplier_norm", "policy", FeatureKind.CONTINUOUS),
        ("ambient_multiplier_norm", "policy", FeatureKind.CONTINUOUS),
        ("hour_sin", "time", FeatureKind.CONTINUOUS),
        ("hour_cos", "time", FeatureKind.CONTINUOUS),
        ("is_fullscreen", "context", FeatureKind.BINARY),
        ("is_quiet_mode", "policy", FeatureKind.BINARY),
        ("is_autonomous_movement_enabled", "policy", FeatureKind.BINARY),
        ("allows_wandering_by_policy", "policy", FeatureKind.BINARY),
        ("allows_ambient_cues_by_policy", "policy", FeatureKind.BINARY),
        ("ctx_unknown", "context_onehot", FeatureKind.ONEHOT),
        ("ctx_development", "context_onehot", FeatureKind.ONEHOT),
        ("ctx_communication", "context_onehot", FeatureKind.ONEHOT),
        ("ctx_browser", "context_onehot", FeatureKind.ONEHOT),
        ("ctx_creative", "context_onehot", FeatureKind.ONEHOT),
        ("ctx_productivity", "context_onehot", FeatureKind.ONEHOT),
        ("ctx_media", "context_onehot", FeatureKind.ONEHOT),
        ("ctx_other", "context_onehot", FeatureKind.ONEHOT),
        ("act_active", "activity_onehot", FeatureKind.ONEHOT),
        ("act_idle", "activity_onehot", FeatureKind.ONEHOT),
        ("act_away", "activity_onehot", FeatureKind.ONEHOT),
        ("act_locked", "activity_onehot", FeatureKind.ONEHOT),
        ("act_sleeping", "activity_onehot", FeatureKind.ONEHOT),
        ("act_unknown", "activity_onehot", FeatureKind.ONEHOT),
        ("is_typing_suppressed", "safety", FeatureKind.BINARY),
        ("is_late_night", "time", FeatureKind.BINARY),
        ("interaction_recency_norm", "interaction", FeatureKind.CONTINUOUS),
    ]
    return [
        FeatureSpec(index=idx, name=name, group=group, kind=kind, min_value=0.0, max_value=1.0)
        for idx, (name, group, kind) in enumerate(raw_specs)
    ]


def canonical_v1_schema() -> FeatureSchema:
    specs = _build_v1_specs()
    lines = [
        "schema_version=1",
        f"classes={','.join(BEHAVIOUR_CLASSES_V1)}",
    ]
    for spec in specs:
        lines.append(
            f"feature={spec.index}:{spec.name}:{spec.group}:{spec.kind.value}:"
            f"{spec.min_value:.6f}:{spec.max_value:.6f}"
        )
    digest = hashlib.sha256("\n".join(lines).encode("utf-8")).hexdigest()
    return FeatureSchema(
        schema_version=1,
        schema_hash=digest,
        behaviour_classes=list(BEHAVIOUR_CLASSES_V1),
        features=specs,
    )


def resolve_default_schema_path() -> Path:
    # backend/echo_core/behaviour_nn/schema.py -> <repo>/Resources/Config/feature_schema.json
    repo_root = Path(__file__).resolve().parents[3]
    return repo_root / "Resources" / "Config" / "feature_schema.json"
