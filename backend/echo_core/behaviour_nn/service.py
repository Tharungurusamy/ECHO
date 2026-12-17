"""Fast CPU-only `torch.inference_mode()` runtime scorer (`PHASE-E Milestone E3`)."""

from __future__ import annotations

import math
import threading
import time
from collections import deque
from dataclasses import dataclass
from pathlib import Path

import torch

from echo_core.behaviour_nn.bundle import (
    BehaviourModelManifest,
    load_verified_bundle,
    resolve_default_model_bundle_dir,
)
from echo_core.behaviour_nn.schema import FeatureSchema
from echo_core.config import EchoCoreConfig


class BehaviourNNError(Exception):
    """Base error raised by `BehaviourNNService`."""


class SchemaHashMismatchError(BehaviourNNError):
    """Raised when incoming request schema hash differs from loaded bundle schema hash."""

    def __init__(self, *, expected_hash: str, received_hash: str) -> None:
        self.expected_hash = expected_hash
        self.received_hash = received_hash
        super().__init__(
            f"Schema hash mismatch: expected {expected_hash}, received {received_hash}"
        )


class InvalidFeatureVectorError(BehaviourNNError):
    """Raised when feature vector dimensionality, finiteness, or range is invalid."""


@dataclass(frozen=True)
class RankedPrediction:
    behaviour_id: str
    probability: float


@dataclass(frozen=True)
class BehaviourScoreResult:
    model_version: str
    schema_version: int
    schema_hash: str
    top_behaviour: str
    confidence: float
    scores: dict[str, float]
    ranked: list[RankedPrediction]
    inference_ms: float


class BehaviourNNService:
    """Thread-safe CPU inference wrapper around a verified versioned `BehaviourMLP` bundle."""

    def __init__(self, bundle_dir: Path, *, expected_schema: FeatureSchema | None = None) -> None:
        model, scaler, schema, manifest = load_verified_bundle(
            bundle_dir, expected_schema=expected_schema
        )
        self.bundle_dir = bundle_dir
        self.model = model
        self.scaler = scaler
        self.schema = schema
        self.manifest: BehaviourModelManifest = manifest
        self._mean_tensor = torch.tensor(scaler.means, dtype=torch.float32).unsqueeze(0)
        self._std_tensor = torch.tensor(scaler.stds, dtype=torch.float32).unsqueeze(0)
        self._temperature = max(1e-3, float(manifest.temperature))
        self._seq_len = max(1, int(manifest.seq_len))
        self._context_lock = threading.Lock()
        self._context_buffer: deque[list[float]] = deque(maxlen=self._seq_len)

        # Warm up CPU PyTorch execution once on startup so first UDS ping hits <5 ms.
        with torch.inference_mode():
            dummy = torch.zeros((1, schema.num_features), dtype=torch.float32)
            _ = self.model.predict_probabilities(dummy, temperature=self._temperature)
            if self.manifest.model_kind == "sequence":
                seq_dummy = torch.zeros(
                    (1, self._seq_len, schema.num_features), dtype=torch.float32
                )
                _ = self.model.predict_probabilities(seq_dummy, temperature=self._temperature)

    def reset_sequence_context(self) -> None:
        with self._context_lock:
            self._context_buffer.clear()

    @classmethod
    def from_config(
        cls,
        config: EchoCoreConfig,
        *,
        model_version: str | None = None,
    ) -> BehaviourNNService | None:
        bundle_dir = resolve_default_model_bundle_dir(config, model_version=model_version)
        if bundle_dir is None:
            return None
        return cls(bundle_dir)

    def score(
        self,
        features: list[float],
        *,
        schema_hash: str,
        schema_version: int = 1,
        append_context: bool = False,
    ) -> BehaviourScoreResult:
        if schema_version != self.schema.schema_version:
            raise InvalidFeatureVectorError(
                f"Unsupported schema_version {schema_version}; "
                f"expected {self.schema.schema_version}"
            )
        if schema_hash != self.schema.schema_hash:
            raise SchemaHashMismatchError(
                expected_hash=self.schema.schema_hash,
                received_hash=schema_hash,
            )
        if len(features) != self.schema.num_features:
            raise InvalidFeatureVectorError(
                f"Expected {self.schema.num_features} features, received {len(features)}"
            )

        for spec in self.schema.features:
            val = features[spec.index]
            if not math.isfinite(val):
                raise InvalidFeatureVectorError(
                    f"Feature[{spec.index}] ({spec.name}) must be finite"
                )
            if val < spec.min_value or val > spec.max_value:
                raise InvalidFeatureVectorError(
                    f"Feature[{spec.index}] ({spec.name})={val} outside "
                    f"[{spec.min_value}, {spec.max_value}]"
                )

        start_ns = time.perf_counter_ns()
        with torch.inference_mode():
            if append_context and self.manifest.model_kind == "sequence":
                with self._context_lock:
                    self._context_buffer.append(list(features))
                    window = list(self._context_buffer)
                x = torch.tensor(window, dtype=torch.float32).unsqueeze(0)
            else:
                x = torch.tensor(features, dtype=torch.float32).unsqueeze(0)
            scaled = (x - self._mean_tensor) / self._std_tensor
            probs = self.model.predict_probabilities(scaled, temperature=self._temperature)[0]
            prob_list = probs.tolist()
        elapsed_ms = (time.perf_counter_ns() - start_ns) / 1_000_000.0

        return self._format_score_result(prob_list, elapsed_ms)

    def score_sequence(
        self,
        sequence_features: list[list[float]],
        *,
        schema_hash: str,
        schema_version: int = 1,
    ) -> BehaviourScoreResult:
        """Score an explicit T-step trajectory `[T, F]` preserving temporal hysteresis."""
        if not sequence_features:
            raise InvalidFeatureVectorError("Sequence must contain at least one feature frame")
        if schema_version != self.schema.schema_version:
            raise InvalidFeatureVectorError(
                f"Unsupported schema_version {schema_version}; "
                f"expected {self.schema.schema_version}"
            )
        if schema_hash != self.schema.schema_hash:
            raise SchemaHashMismatchError(
                expected_hash=self.schema.schema_hash,
                received_hash=schema_hash,
            )
        for frame in sequence_features[-self._seq_len :]:
            if len(frame) != self.schema.num_features:
                raise InvalidFeatureVectorError(
                    f"Expected {self.schema.num_features} features, received {len(frame)}"
                )
        start_ns = time.perf_counter_ns()
        with torch.inference_mode():
            x = torch.tensor(sequence_features[-self._seq_len :], dtype=torch.float32).unsqueeze(0)
            scaled = (x - self._mean_tensor) / self._std_tensor
            probs = self.model.predict_probabilities(scaled, temperature=self._temperature)[0]
            prob_list = probs.tolist()
        elapsed_ms = (time.perf_counter_ns() - start_ns) / 1_000_000.0
        return self._format_score_result(prob_list, elapsed_ms)

    def _format_score_result(
        self,
        prob_list: list[float],
        elapsed_ms: float,
    ) -> BehaviourScoreResult:

        scores: dict[str, float] = {}
        ranked: list[RankedPrediction] = []
        for cls_name, raw_prob in zip(self.schema.behaviour_classes, prob_list, strict=True):
            bounded = min(1.0, max(0.0, float(raw_prob)))
            scores[cls_name] = round(bounded, 6)
            ranked.append(RankedPrediction(behaviour_id=cls_name, probability=round(bounded, 6)))

        ranked.sort(key=lambda item: item.probability, reverse=True)
        top = ranked[0]
        return BehaviourScoreResult(
            model_version=self.manifest.model_version,
            schema_version=self.schema.schema_version,
            schema_hash=self.schema.schema_hash,
            top_behaviour=top.behaviour_id,
            confidence=top.probability,
            scores=scores,
            ranked=ranked,
            inference_ms=round(elapsed_ms, 4),
        )
